-- FS25_ServerRules - "Unser Hof": second goal of the month, for all farms together (0.18.0).
-- It exists only while at least two farms with players are there. Every farm adds what it sells or the
-- contracts it finishes. When the goal is reached, a small bonus is split by what each farm added.
-- Missing it costs nothing. Counted by the server; the farm's own goal is in ServerRulesBoardGoal.lua.

ServerRulesBoardCommon = {}
local C = ServerRulesBoardCommon
local G = ServerRulesBoardGoal
local B = ServerRulesBoard
local D = ServerRulesBoardData
local function T(key, ...) return D.text(key, ...) end

C.MIN_FARM, C.MIN_SALES, C.MAX_SALES = 20000, 40000, 1000000
C.MIN_POT, C.MAX_POT = 4000, 40000
C.MIN_SHARE = 500       -- everybody who helped gets at least this
C.PER_CONTRACT = 1500

function C.reset()
    C.goal = nil        -- { month, kind, target, pot, done, parts = farmId -> amount, paid = farmId -> money }
    C.lastKind = nil
    C.wins = 0
    C.seen = {}         -- farmId -> last month in which a player of the farm was online
end
C.reset()

local function clamp(v, low, high) return math.max(low, math.min(high, v)) end

local function farmExists(farmId)
    return B.isRealFarm(farmId) and (g_farmManager == nil or g_farmManager:getFarmById(farmId) ~= nil)
end

---Farms that had a player online in this or the last month (sorted)
function C.activeFarms(month)
    local list = {}
    for farmId, last in pairs(C.seen) do
        if last >= month - 1 and farmExists(farmId) then list[#list + 1] = farmId end
    end
    table.sort(list)
    return list
end

local function total(parts)
    local sum = 0
    for _, v in pairs(parts) do sum = sum + v end
    return sum
end

---Sales of a farm: this month, last month
local function salesOf(farmId, month)
    local g = G.farms[farmId]
    if g == nil then return 0, 0 end
    if g.salesMonth == month then return g.sales or 0, g.prevSales or 0 end
    return 0, g.salesMonth == month - 1 and g.sales or 0
end

---Makes the goal of this month for these farms
function C.next(farms, month)
    local members, mayContract, last, parts = 0, 0, 0, {}
    for _, farmId in ipairs(farms) do
        members = members + G.members(farmId)
        if G.contractsAllowed(farmId) then mayContract = mayContract + 1 end
        local now, before = salesOf(farmId, month)
        last = last + math.max(C.MIN_FARM, before)
        if now > 0 then parts[farmId] = now end
    end
    local goal = { month = month, done = false, parts = parts, paid = {} }
    if C.lastKind == "sales" and mayContract >= 2 then
        goal.kind, goal.parts = "missions", {}
        goal.target = clamp(members + #farms, 4, 12)
        goal.pot = goal.target * C.PER_CONTRACT
    else
        goal.kind = "sales"
        goal.target = clamp(math.floor(last * 1.1 / 1000 + 0.5) * 1000, C.MIN_SALES, C.MAX_SALES)
        goal.pot = clamp(math.floor(goal.target * 0.05 / 500 + 0.5) * 500, C.MIN_POT, C.MAX_POT)
    end
    C.goal, C.lastKind = goal, goal.kind
    return goal
end

---What a farm gets of the bonus
function C.share(goal, farmId)
    local part, sum = goal.parts[farmId] or 0, total(goal.parts)
    if part <= 0 or sum <= 0 then return 0 end
    return math.max(C.MIN_SHARE, math.floor(goal.pot * part / sum / 100 + 0.5) * 100)
end

---Server, once per cycle. online = farms with a player in the game (list). Returns { farmId, message } for the players.
function C.update(online)
    local out, month = {}, G.month()
    if month == nil or not G.enabled() then return out end
    for _, farmId in ipairs(online or {}) do C.seen[farmId] = month end
    local goal = C.goal
    if goal ~= nil then
        for farmId in pairs(goal.parts) do
            if not farmExists(farmId) then goal.parts[farmId] = nil end
        end
    end
    local active = C.activeFarms(month)
    local function tell(...)
        for _, farmId in ipairs(active) do out[#out + 1] = { farmId, { ... } } end
    end
    -- also when it was reached just before the month ended
    if goal ~= nil and not goal.done and total(goal.parts) >= goal.target then
        goal.done, C.wins = true, C.wins + 1
        for _, farmId in ipairs(active) do
            if (goal.parts[farmId] or 0) <= 0 then out[#out + 1] = { farmId, { "sr_common_doneOthers" } } end
        end
        for farmId in pairs(goal.parts) do
            local money = C.share(goal, farmId)
            if money > 0 then
                goal.paid[farmId] = money
                G.pay(farmId, money)
                out[#out + 1] = { farmId, { "sr_common_done", D.thousands(money) } }
            end
        end
    end
    if goal ~= nil and goal.month ~= month then goal, C.goal = nil, nil end
    if goal ~= nil and not goal.done and #active < 2 then goal, C.goal = nil, nil end
    if goal == nil and #active >= 2 and not G.phasingOut() then
        goal = C.next(active, month)
        tell("sr_common_new_" .. goal.kind, D.thousands(goal.target), D.thousands(goal.pot))
    end
    return out
end

---Server: a farm sold something ("sales") or finished a contract ("missions")
function C.add(farmId, kind, amount)
    local goal = C.goal
    if goal == nil or goal.done or goal.kind ~= kind or goal.month ~= G.month() or not B.isRealFarm(farmId) then return end
    goal.parts[farmId] = (goal.parts[farmId] or 0) + amount
end

---A farm was deleted: its share is gone, a new farm with the same number starts fresh
function C.onFarmDeleted(farmId)
    C.seen[farmId] = nil
    if C.goal ~= nil then C.goal.parts[farmId], C.goal.paid[farmId] = nil, nil end
end

---------------------------------------------------------------------------------------------------
-- savegame (inside serverRules-board.xml)

function C.save(xml, root)
    local key = root .. ".common"
    setXMLInt(xml, key .. "#wins", C.wins)
    setXMLString(xml, key .. "#lastKind", C.lastKind or "")
    local goal = C.goal
    if goal ~= nil then
        setXMLInt(xml, key .. "#month", goal.month)
        setXMLString(xml, key .. "#kind", goal.kind)
        setXMLInt(xml, key .. "#target", goal.target)
        setXMLInt(xml, key .. "#pot", goal.pot)
        setXMLBool(xml, key .. "#done", goal.done == true)
    end
    local farms = {}
    for farmId in pairs(C.seen) do farms[farmId] = true end
    for farmId in pairs(goal ~= nil and goal.parts or {}) do farms[farmId] = true end
    local n = 0
    for farmId in pairs(farms) do
        local fKey = string.format("%s.farm(%d)", key, n)
        setXMLInt(xml, fKey .. "#farmId", farmId)
        setXMLInt(xml, fKey .. "#seen", C.seen[farmId] or 0)
        setXMLString(xml, fKey .. "#part", string.format("%.0f", goal ~= nil and goal.parts[farmId] or 0))
        setXMLInt(xml, fKey .. "#paid", goal ~= nil and goal.paid[farmId] or 0)
        n = n + 1
    end
end

function C.load(xml, root)
    local key = root .. ".common"
    if not hasXMLProperty(xml, key) then return end
    C.wins = getXMLInt(xml, key .. "#wins") or 0
    local lastKind = getXMLString(xml, key .. "#lastKind")
    C.lastKind = (lastKind == "sales" or lastKind == "missions") and lastKind or nil
    local kind, month, target = getXMLString(xml, key .. "#kind"), getXMLInt(xml, key .. "#month"), getXMLInt(xml, key .. "#target")
    if (kind == "sales" or kind == "missions") and month ~= nil and (target or 0) > 0 then
        C.goal = { kind = kind, month = month, target = target, pot = getXMLInt(xml, key .. "#pot") or 0,
            done = getXMLBool(xml, key .. "#done") == true, parts = {}, paid = {} }
    end
    local n = 0
    while true do
        local fKey = string.format("%s.farm(%d)", key, n)
        if not hasXMLProperty(xml, fKey) then break end
        local farmId = getXMLInt(xml, fKey .. "#farmId")
        if farmId ~= nil then
            local seen = getXMLInt(xml, fKey .. "#seen") or 0
            if seen > 0 then C.seen[farmId] = seen end
            if C.goal ~= nil then
                local part, paid = tonumber(getXMLString(xml, fKey .. "#part") or "") or 0, getXMLInt(xml, fKey .. "#paid") or 0
                if part > 0 then C.goal.parts[farmId] = part end
                if paid > 0 then C.goal.paid[farmId] = paid end
            end
        end
        n = n + 1
    end
end

---------------------------------------------------------------------------------------------------
-- record and display

---Y, kind, target, pot, done, wins, own share of the bonus, then farm name and part one after the other (own farm first)
function C.record(farmId)
    local goal = C.goal
    if goal == nil or not G.enabled() or goal.month ~= G.month() then return nil end
    local list = {}
    for id, part in pairs(goal.parts) do
        local farm = g_farmManager ~= nil and g_farmManager:getFarmById(id) or nil
        list[#list + 1] = { id = id, name = farm ~= nil and tostring(farm.name) or "-", part = math.floor(part) }
    end
    table.sort(list, function(a, b)
        if (a.id == farmId) ~= (b.id == farmId) then return a.id == farmId end
        if a.part ~= b.part then return a.part > b.part end
        return a.id < b.id
    end)
    local record = { "Y", goal.kind, goal.target, goal.pot, goal.done and "1" or "0", C.wins,
        goal.done and (goal.paid[farmId] or 0) or C.share(goal, farmId), goal.parts[farmId] ~= nil and "1" or "0" }
    for i = 1, math.min(#list, 16) do
        record[#record + 1] = list[i].name
        record[#record + 1] = list[i].part
    end
    return record
end

function C.fromRecord(x)
    local c = { kind = x[2], target = tonumber(x[3]) or 1, pot = tonumber(x[4]) or 0, done = x[5] == "1", wins = tonumber(x[6]) or 0,
        share = tonumber(x[7]) or 0, takesPart = x[8] == "1", farms = {}, progress = 0 }
    for i = 9, #x - 1, 2 do
        local part = tonumber(x[i + 1]) or 0
        c.farms[#c.farms + 1] = { name = x[i], part = part }
        c.progress = c.progress + part
    end
    return c
end

---Entry of the list "to do"
function C.entry(c, last)
    local money = c.kind == "sales"
    local function amount(v) return money and T("sr_goal_money", D.thousands(v)) or D.thousands(v) end
    local state = c.done and T("sr_goal_reached")
        or T(money and "sr_goal_ofMoney" or "sr_goal_of", D.thousands(math.min(c.progress, c.target)), D.thousands(c.target))
    local percent = math.floor(math.min(1, c.progress / math.max(1, c.target)) * 100)
    local rows = {
        { "row", T("sr_board_progress"), c.done and state or state .. " (" .. percent .. " %)", nil, c.done and "good" or nil },
        { "row", T("sr_common_pot"), T("sr_goal_money", D.thousands(c.pot)) },
        { "row", T(c.done and "sr_common_got" or "sr_common_share"), c.takesPart and T("sr_goal_money", D.thousands(c.share)) or T("sr_common_nothingYet"), nil, c.takesPart and "good" or nil },
    }
    if c.wins > 0 then rows[#rows + 1] = { "row", T("sr_goal_wins"), tostring(c.wins) } end
    if #c.farms > 0 then
        rows[#rows + 1] = { "header", T("sr_common_parts"), "", "" }
        for i, farm in ipairs(c.farms) do
            rows[#rows + 1] = { "three", i == 1 and c.takesPart and T("sr_common_you", farm.name) or farm.name, amount(farm.part),
                math.floor(farm.part / math.max(1, c.progress) * 100 + 0.5) .. " %" }
        end
    end
    rows[#rows + 1] = { "text", "" }
    rows[#rows + 1] = { "text", T(c.done and (last and "sr_goal_lastDone" or "sr_common_help_done") or "sr_common_help_" .. c.kind) }
    if not c.done then rows[#rows + 1] = { "text", T(last and "sr_goal_last" or "sr_common_help") } end
    return { key = "commonGoal", title = T("sr_common_" .. c.kind, D.thousands(c.target)), status = state, color = c.done and "good" or nil, rows = rows }
end
