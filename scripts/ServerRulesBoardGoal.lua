-- FS25_ServerRules - "Unser Hof": goal of the month of one farm (all its members count, every farm has its own).
-- The goal of all farms together is in ServerRulesBoardCommon.lua.
-- The server picks and counts it; reaching it pays a small bonus once, missing it costs nothing.

ServerRulesBoardGoal = {}
local G = ServerRulesBoardGoal
local B = ServerRulesBoard
local D = ServerRulesBoardData
local function T(key, ...) return D.text(key, ...) end

-- income that counts as "sold" (names of the farm statistics)
G.SALES = { harvestIncome = true, soldProducts = true, soldMilk = true, soldBales = true, soldWood = true, soldAnimals = true, incomeBga = true }
G.MIN_SALES, G.MAX_SALES = 20000, 400000

function G.reset()
    -- farmId -> { month, kind, target, progress, reward, done, wins, streak, sales, salesMonth, prevSales, bought }
    G.farms = {}
end
G.reset()

function G.enabled()
    return B.settings().enabled ~= false and B.settings().goals ~= false
end

local function clamp(v, low, high) return math.max(low, math.min(high, v)) end

---Running number of the month; nil without a calendar
function G.month()
    local env = g_currentMission ~= nil and g_currentMission.environment or nil
    if env == nil or env.currentPeriod == nil then return nil end
    return (env.currentYear or 0) * 12 + env.currentPeriod
end

function G.members(farmId)
    local farm = g_farmManager ~= nil and g_farmManager:getFarmById(farmId) or nil
    local n = 0
    for _ in pairs(farm ~= nil and type(farm.players) == "table" and farm.players or {}) do n = n + 1 end
    return n
end

local function countRunning(snap)
    local n = 0
    for _, p in ipairs(snap.productions or {}) do
        if p.anyRunning or p.state == "running" then n = n + 1 end
    end
    return n
end

---May the farm take contracts at all? (role with "missions default=deny" and no exception)
function G.contractsAllowed(farmId)
    local R = ServerRulesRoles
    local role = R ~= nil and R.getRoleOfFarm ~= nil and R.getRoleOfFarm(farmId) or nil
    if role == nil or role.missionsDefault ~= "deny" or R.getMode() ~= "block" then return true end
    for _, rule in ipairs(role.missionRules or {}) do
        if rule.action == "allow" then return true end
    end
    return false
end

---Which goals fit the farm now: kind -> { target, reward }
function G.options(farmId, snap, lastSales)
    local o = {}
    local count = clamp(G.members(farmId) + 1, 2, 5)
    if G.contractsAllowed(farmId) then o.missions = { count, count * 1500 } end
    local nProductions, running = #(snap.productions or {}), countRunning(snap)
    if nProductions >= 2 and running < nProductions then
        local target = math.min(nProductions, running + 3)
        o.factories = { target, math.min(10000, (target - running) * 2500) }
    end
    if nProductions + #(snap.fields or {}) + #(snap.stables or {}) > 0 then
        local target = (lastSales or 0) * 1.2
        if target <= 0 then
            local ha = 0
            for _, f in ipairs(snap.fields or {}) do ha = ha + (f.area or 0) end
            target = G.MIN_SALES + ha * 5000
        end
        target = clamp(math.floor(target / 1000 + 0.5) * 1000, G.MIN_SALES, G.MAX_SALES)
        o.sales = { target, clamp(math.floor(target * 0.05 / 500 + 0.5) * 500, 2000, 20000) }
    end
    return o
end

local function pick(options, last)
    local list = {}
    for _, kind in ipairs({ "factories", "missions", "sales" }) do
        if options[kind] ~= nil and kind ~= last then list[#list + 1] = kind end
    end
    if #list == 0 then return options[last or ""] ~= nil and last or nil end
    return list[math.random(1, #list)]
end

function G.next(farmId, old, snap, month)
    old = old or {}
    -- something may have been sold in the new month before the first look at the farm
    local lastSales, sales = old.sales, 0
    if old.salesMonth == month then lastSales, sales = old.prevSales, old.sales end
    local options = G.options(farmId, snap, lastSales)
    local kind = pick(options, old.kind)
    local goal = kind ~= nil and options[kind] or { 0, 0 }
    local g = {
        month = month, kind = kind, target = goal[1], reward = goal[2], progress = kind == "sales" and sales or 0, done = false,
        wins = old.wins or 0, sales = sales, salesMonth = month, prevSales = lastSales or 0,
        bought = old.salesMonth == month and old.bought or 0,
        streak = old.done and old.month == month - 1 and old.streak or 0, -- months in a row
    }
    G.farms[farmId] = g
    return g
end

function G.pay(farmId, amount)
    if g_currentMission.addMoney ~= nil and MoneyType ~= nil and MoneyType.OTHER ~= nil then
        g_currentMission:addMoney(amount, farmId, MoneyType.OTHER, true, true)
    end
end

---Server, every look at the farm: new month, progress, bonus. Returns the messages for the farm.
function G.update(farmId, snap)
    local out, month = {}, G.month()
    if month == nil or not G.enabled() then return out end
    local g = G.farms[farmId]
    local function settle()
        if g.done or g.progress < g.target then return end
        g.done, g.progress = true, g.target
        g.wins, g.streak = g.wins + 1, g.streak + 1
        G.pay(farmId, g.reward)
        out[#out + 1] = { "sr_goal_done", D.thousands(g.reward) }
    end
    if g == nil or g.kind == nil or g.month ~= month then
        -- reached just before the month ended or while nobody was online: the bonus still comes
        if g ~= nil and g.kind ~= nil then settle() end
        g = G.next(farmId, g, snap, month)
        if g.kind == nil then return out end -- nothing fits this farm yet
        out[#out + 1] = { "sr_goal_new_" .. g.kind, D.thousands(g.target), D.thousands(g.reward) }
    end
    if g.kind == "factories" and not g.done then g.progress = countRunning(snap) end
    settle()
    return out
end

---Server: money came in. Buying animals counts against the goal: buying and selling the same animals is no sale
function G.onMoney(farm, amount, moneyType)
    local statistic = type(moneyType) == "table" and moneyType.statistic or ""
    local isPurchase = statistic == "newAnimalsCost" and type(amount) == "number" and amount < 0
    if g_server == nil or type(amount) ~= "number" or not isPurchase and (amount <= 0 or not G.SALES[statistic]) then return end
    local farmId = farm.farmId
    if not B.isRealFarm(farmId) then return end
    local g = G.farms[farmId]
    if g == nil then
        g = { sales = 0 }
        G.farms[farmId] = g
    end
    local month = G.month()
    if g.salesMonth ~= month then g.prevSales, g.sales, g.salesMonth, g.bought = g.sales or 0, 0, month, 0 end
    -- bought = animals bought this month that no sale has paid for yet: the next sales cover them first
    if amount < 0 then
        local covered = math.min(g.sales or 0, -amount)
        g.bought, amount = (g.bought or 0) - amount - covered, -covered
    else
        local covered = math.min(g.bought or 0, amount)
        g.bought, amount = (g.bought or 0) - covered, amount - covered
    end
    if amount == 0 then return end
    g.sales = (g.sales or 0) + amount
    if g.kind == "sales" and g.month == month and not g.done then g.progress = math.max(0, g.progress + amount) end
    ServerRulesBoardCommon.add(farmId, "sales", amount)
end

---Server: a contract is finished
function G.onMissionFinished(mission, finishState)
    if g_server == nil or mission == nil or MissionFinishState == nil or finishState ~= MissionFinishState.SUCCESS then return end
    ServerRulesBoardCommon.add(mission.farmId, "missions", 1)
    local g = G.farms[mission.farmId or 0]
    if g ~= nil and g.kind == "missions" and g.month == G.month() and not g.done then g.progress = g.progress + 1 end
end

---A farm was deleted: a new farm with the same number starts fresh
function G.onFarmDeleted(farmId)
    if farmId == nil then return end
    G.farms[farmId], B.custom[farmId], B.claims[farmId], B.farms[farmId], B.fieldStates[farmId] = nil, nil, nil, nil, nil
    ServerRulesBoardCommon.onFarmDeleted(farmId)
end

function G.install()
    if g_messageCenter ~= nil and MissionFinishedEvent ~= nil then
        g_messageCenter:subscribe(MissionFinishedEvent, function(_, ...) G.onMissionFinished(...) end, G)
    end
    if g_messageCenter ~= nil and MessageType ~= nil and MessageType.FARM_DELETED ~= nil then
        g_messageCenter:subscribe(MessageType.FARM_DELETED, function(_, farmId) G.onFarmDeleted(farmId) end, G)
    end
end

function G.uninstall()
    if g_messageCenter ~= nil then g_messageCenter:unsubscribeAll(G) end
end

if Farm ~= nil and Farm.changeBalance ~= nil then
    Farm.changeBalance = Utils.appendedFunction(Farm.changeBalance, function(farm, amount, moneyType)
        pcall(G.onMoney, farm, amount, moneyType)
    end)
end

---------------------------------------------------------------------------------------------------
-- savegame (inside serverRules-board.xml)

local INTS = { "month", "target", "reward", "wins", "streak", "salesMonth", "bought" }

function G.save(xml, root)
    local n = 0
    for farmId, g in pairs(G.farms) do
        local key = string.format("%s.goal(%d)", root, n)
        setXMLInt(xml, key .. "#farmId", farmId)
        for _, name in ipairs(INTS) do setXMLInt(xml, key .. "#" .. name, math.floor(g[name] or 0)) end
        setXMLString(xml, key .. "#kind", g.kind or "")
        setXMLString(xml, key .. "#progress", string.format("%.0f", g.progress or 0))
        setXMLString(xml, key .. "#sales", string.format("%.0f", g.sales or 0))
        setXMLString(xml, key .. "#prevSales", string.format("%.0f", g.prevSales or 0))
        setXMLBool(xml, key .. "#done", g.done == true)
        n = n + 1
    end
end

function G.load(xml, root)
    local n = 0
    while true do
        local key = string.format("%s.goal(%d)", root, n)
        if not hasXMLProperty(xml, key) then break end
        local farmId = getXMLInt(xml, key .. "#farmId")
        if farmId ~= nil then
            local g = { kind = getXMLString(xml, key .. "#kind"), done = getXMLBool(xml, key .. "#done") == true,
                progress = tonumber(getXMLString(xml, key .. "#progress") or "") or 0, sales = tonumber(getXMLString(xml, key .. "#sales") or "") or 0,
                prevSales = tonumber(getXMLString(xml, key .. "#prevSales") or "") or 0 }
            for _, name in ipairs(INTS) do g[name] = getXMLInt(xml, key .. "#" .. name) or 0 end
            if g.kind ~= "missions" and g.kind ~= "sales" and g.kind ~= "factories" then g.kind = nil end
            G.farms[farmId] = g
        end
        n = n + 1
    end
end

---------------------------------------------------------------------------------------------------
-- record and display

function G.record(farmId)
    local g = G.farms[farmId]
    if g == nil or g.kind == nil or not G.enabled() then return nil end
    return "Z", g.kind, g.target, math.floor(g.progress), g.reward, g.done and "1" or "0", g.wins, g.streak
end

function G.fromRecord(x)
    return { kind = x[2], target = tonumber(x[3]) or 1, progress = tonumber(x[4]) or 0, reward = tonumber(x[5]) or 0, done = x[6] == "1",
        wins = tonumber(x[7]) or 0, streak = tonumber(x[8]) or 0 }
end

---Entry of the list "to do"
function G.entry(g)
    local target, progress = D.thousands(g.target), D.thousands(math.min(g.progress, g.target))
    local state = g.done and T("sr_goal_reached") or T(g.kind == "sales" and "sr_goal_ofMoney" or "sr_goal_of", progress, target)
    local percent = math.floor(math.min(1, g.progress / math.max(1, g.target)) * 100)
    local rows = {
        { "row", T("sr_board_progress"), g.done and state or state .. " (" .. percent .. " %)", nil, g.done and "good" or nil },
        { "row", T("sr_goal_reward"), T("sr_goal_money", D.thousands(g.reward)) },
    }
    if g.wins > 0 then rows[#rows + 1] = { "row", T("sr_goal_wins"), tostring(g.wins) } end
    if g.streak > 1 then rows[#rows + 1] = { "row", T("sr_goal_streak"), T("sr_goal_months", g.streak), nil, "good" } end
    rows[#rows + 1] = { "text", "" }
    rows[#rows + 1] = { "text", T(g.done and "sr_goal_help_done" or "sr_goal_help_" .. g.kind) }
    if not g.done then rows[#rows + 1] = { "text", T("sr_goal_help") } end
    rows[#rows + 1] = { "text", T("sr_goal_who") }
    return { key = "goal", title = T("sr_goal_" .. g.kind, target), status = state, color = g.done and "good" or nil, rows = rows }
end
