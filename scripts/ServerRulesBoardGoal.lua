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

-- side goals of a month (two next to the main goal) and the special task of the winter (replaces one of them)
G.SIDE = {
    wood = { target = 5000, reward = 1500, money = true },
    forest = { target = 1, reward = 1500 },
    products = { target = 8000, reward = 1500, money = true },
    animals = { target = 5000, reward = 1000, money = true },
    bales = { target = 4000, reward = 1000, money = true },
    variety = { target = 2, reward = 1500 },
    pair = { target = 2, reward = 1500 },
    winterwood = { target = 12000, reward = 3000, money = true, special = true },
    winterjobs = { target = 3, reward = 3000, special = true },
    -- litres sold at a selling station; only drawn when the farm has the good or a building that makes it
    stone = { target = 5000, reward = 2000 },
    garden = { target = 3000, reward = 2000 },
    honey = { target = 300, reward = 2000 },
    fish = { target = 1000, reward = 2000 },
}
local SIDE_ORDER = { "wood", "forest", "products", "animals", "bales", "variety", "pair", "stone", "garden", "honey", "fish" }

local function set(words)
    local out = {}
    for word in string.gmatch(words, "%S+") do out[word] = true end
    return out
end
G.GOODS = {
    stone = set("STONE GRAVEL GRAVEL_FINE"),
    garden = set("LETTUCE TOMATO STRAWBERRY SPINACH SPRING_ONION NAPACABBAGE CHILLI GARLIC CUCUMBER GREENPEPPER ENOKI OYSTER RASPBERRY RASPBERRY_PALLET"),
    honey = set("HONEY"),
    fish = set("FISH HM_SMOKEDFISH"),
}
local WINTER_FIRST = { wood = true, forest = true, products = true, winterwood = true }
-- counted per month for the side goals
local COUNTS = { "wood", "products", "milk", "stock", "bales", "jobs", "forest", "stone", "garden", "honey", "fish" }

function G.reset()
    -- farmId -> { month, kind, target, progress, reward, done, wins, streak, sales, salesMonth, prevSales, bought,
    --             boughtOld, stockOld (animals bought the month before), extraMonth, extra = { { kind, target, progress, reward, done } }, sonderJahr, countMonth, count, jobKinds }
    G.farms = {}
end
G.reset()

function G.enabled()
    return B.settings().enabled ~= false and B.settings().goals ~= false
end

---Goals run out as soon as the village board runs on the server: its engine (another mod, no dependency) sets
-- g_currentMission.hofBrettAktiv = true. No new goals then; running ones are counted and paid until the month ends.
function G.phasingOut()
    return g_currentMission ~= nil and g_currentMission.hofBrettAktiv == true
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

---May the farm take every kind of contract?
function G.contractsFree(farmId)
    local R = ServerRulesRoles
    local role = R ~= nil and R.getRoleOfFarm ~= nil and R.getRoleOfFarm(farmId) or nil
    return role == nil or role.missionsDefault ~= "deny" or R.getMode() ~= "block"
end

local function isForestJob(name)
    name = string.lower(tostring(name or ""))
    return name:find("deadwood", 1, true) ~= nil or name:find("treetransport", 1, true) ~= nil
end

local function missionType(mission)
    return type(mission) == "table" and type(mission.type) == "table" and mission.type.name or nil
end

---Is a forest contract offered or running at the moment?
function G.forestOffered()
    for _, mission in pairs(g_missionManager ~= nil and g_missionManager.missions or {}) do
        if isForestJob(missionType(mission)) then return true end
    end
    return false
end

local function fillName(index)
    local t = g_fillTypeManager ~= nil and g_fillTypeManager.getFillTypeByIndex ~= nil and g_fillTypeManager:getFillTypeByIndex(tonumber(index) or -1) or nil
    return t ~= nil and t.name or nil
end

---Which of the groups of G.GOODS does the farm have: in store, made in an own building, on the fields or from hives
function G.reachable(farmId, snap)
    local names = {}
    pcall(function()
        for name in pairs(ServerRulesBoardRecipes.stock(farmId)) do names[name] = true end
    end)
    for _, p in ipairs(snap.productions or {}) do
        for _, r in ipairs(p.recipes or {}) do
            for _, o in ipairs(r.outputs or {}) do
                local name = fillName(o.ft)
                if name ~= nil then names[name] = true end
            end
        end
    end
    for _, f in ipairs(snap.fields or {}) do
        if f.stones then names.STONE = true end
    end
    pcall(function()
        for _, p in pairs(g_currentMission.placeableSystem.placeables) do
            if p.spec_beehive ~= nil and p:getOwnerFarmId() == farmId then names.HONEY = true end
        end
    end)
    local out = {}
    for kind, goods in pairs(G.GOODS) do
        for name in pairs(names) do
            if goods[name] then out[kind] = true end
        end
    end
    return out
end

---Side goals the farm can reach this month
function G.sideOptions(farmId, snap, period, mainKind)
    local free = G.contractsFree(farmId)
    local can = {
        wood = period >= 9 or period <= 2,
        forest = free and G.forestOffered(),
        products = #(snap.productions or {}) > 0,
        animals = #(snap.stables or {}) > 0,
        bales = period >= 3 and #(snap.fields or {}) > 0,
        variety = period <= 9 and free,
        pair = mainKind ~= "missions" and G.contractsAllowed(farmId),
    }
    for kind, yes in pairs(G.reachable(farmId, snap)) do can[kind] = yes end
    local list = {}
    for _, kind in ipairs(SIDE_ORDER) do
        if can[kind] then list[#list + 1] = kind end
    end
    return list
end

-- goals that would count the same thing twice
local CLASH = { pair = { variety = true }, variety = { pair = true }, winterwood = { wood = true }, winterjobs = { pair = true, variety = true } }

---Picks the side goals of this month: a fixed number out of farm and month, no chance
function G.nextExtra(farmId, g, snap, month)
    local env = g_currentMission.environment
    local period, year = env.currentPeriod, env.currentYear or 0
    local winter = period >= 10
    local hash = farmId * 7919 + month * 104729 + year * 7 -- the year: not the same goals every spring
    local rest = G.sideOptions(farmId, snap, period, g.kind)
    local extra, winterDone = {}, false
    local function add(kind)
        local def = G.SIDE[kind]
        winterDone = winterDone or WINTER_FIRST[kind] == true
        extra[#extra + 1] = { kind = kind, target = def.target, reward = def.reward, progress = 0, done = false }
        for i = #rest, 1, -1 do
            if rest[i] == kind or CLASH[kind] ~= nil and CLASH[kind][rest[i]] then table.remove(rest, i) end
        end
    end
    local function take(number)
        local pool = {}
        for _, kind in ipairs(rest) do
            if winter and not winterDone and WINTER_FIRST[kind] then pool[#pool + 1] = kind end
        end
        if #pool == 0 then pool = rest end
        if #pool > 0 then add(pool[number % #pool + 1]) end
    end
    if winter and hash % 3 == 0 and g.sonderJahr ~= year then
        local jobs = G.contractsFree(farmId) and (farmId + year) % 2 == 0
        add(jobs and "winterjobs" or "winterwood")
        g.sonderJahr = year
        take(math.floor(hash / 7))
    else
        take(hash)
        take(math.floor(hash / 7))
    end
    g.extra, g.extraMonth = extra, month
    G.refresh(g)
    return extra
end

local function counted(g, kind)
    local c = g.count
    if kind == "wood" or kind == "winterwood" then return c.wood end
    if kind == "animals" then return c.milk + math.max(0, c.stock) end
    if kind == "pair" or kind == "winterjobs" then return c.jobs end
    if kind == "variety" then
        local n = 0
        for _ in pairs(g.jobKinds) do n = n + 1 end
        return n
    end
    return c[kind] or 0
end

---Progress of the side goals out of what was counted in their month
function G.refresh(g)
    if g.count == nil or g.countMonth ~= g.extraMonth then return end
    for _, e in ipairs(g.extra or {}) do
        if not e.done then e.progress = math.max(0, counted(g, e.kind)) end
    end
end

---New month of the sales: animals bought last month and not yet paid for by sales go along, for one month only
local function carried(g, month)
    if g.salesMonth == month then return g.bought or 0, g.boughtOld or 0 end
    return 0, g.salesMonth == month - 1 and g.bought or 0
end

---The farm with the counters of the current month
local function tally(farmId)
    local g = G.farms[farmId]
    if g == nil then
        g = { sales = 0 }
        G.farms[farmId] = g
    end
    local month = G.month()
    if g.count == nil or g.countMonth ~= month then
        -- animals bought last month and not sold again still count against the animal goal
        g.stockOld = g.count ~= nil and month ~= nil and g.countMonth == month - 1 and math.max(0, -g.count.stock) or 0
        g.count, g.jobKinds, g.countMonth = {}, {}, month
        for _, name in ipairs(COUNTS) do g.count[name] = 0 end
    end
    return g
end

local COUNT_BY = { soldWood = "wood", soldProducts = "products", soldMilk = "milk", soldAnimals = "stock", newAnimalsCost = "stock", soldBales = "bales" }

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
    local bought, boughtOld = carried(old, month)
    local options = G.options(farmId, snap, lastSales)
    local kind = pick(options, old.kind)
    local goal = kind ~= nil and options[kind] or { 0, 0 }
    local g = {
        month = month, kind = kind, target = goal[1], reward = goal[2], progress = kind == "sales" and sales or 0, done = false,
        wins = old.wins or 0, sales = sales, salesMonth = month, prevSales = lastSales or 0,
        bought = bought, boughtOld = boughtOld, stockOld = old.stockOld,
        streak = old.done and old.month == month - 1 and old.streak or 0, -- months in a row
        extraMonth = old.extraMonth, extra = old.extra, sonderJahr = old.sonderJahr,
        countMonth = old.countMonth, count = old.count, jobKinds = old.jobKinds,
    }
    G.farms[farmId] = g
    return g
end

function G.pay(farmId, amount)
    if g_currentMission.addMoney ~= nil and MoneyType ~= nil and MoneyType.OTHER ~= nil then
        g_currentMission:addMoney(amount, farmId, MoneyType.OTHER, true, true)
    end
end

---Title of a goal, main or side
function G.title(kind, target)
    local title = T("sr_goal_" .. kind, D.thousands(target))
    local def = G.SIDE[kind]
    if def ~= nil and def.special then return T("sr_goal_special", title) end
    return title
end

---Text of the one message for all new goals: { "sr_goal_newAll", "kind:target", ... }
-- One line without a break on the screen: the title of a single goal, else only their number.
function G.newText(message)
    local titles, special = {}, false
    for i = 2, #message do
        local kind, target = string.match(message[i], "^(%a+):(%d+)$")
        if kind ~= nil then
            titles[#titles + 1] = G.title(kind, tonumber(target))
            special = special or G.SIDE[kind] ~= nil and G.SIDE[kind].special == true
        end
    end
    if #titles == 1 then
        local text = T("sr_goal_newOne", titles[1])
        return B.textLength(text) <= B.NOTICE_MAX and text or titles[1]
    end
    return T(special and "sr_goal_newManySpecial" or "sr_goal_newMany", tostring(#titles))
end

---Server, every look at the farm: new month, progress, bonus. Returns the messages for the farm.
function G.update(farmId, snap)
    local out, month = {}, G.month()
    if month == nil or not G.enabled() then return out end
    local g = G.farms[farmId]
    local function reward(x)
        x.done, x.progress = true, x.target
        G.pay(farmId, x.reward)
        ServerRulesGuide.mark(farmId, "g")
        out[#out + 1] = { "sr_goal_done", D.thousands(x.reward) }
    end
    local function settle()
        if g.done or g.progress < g.target then return end
        g.wins, g.streak = g.wins + 1, g.streak + 1
        reward(g)
    end
    local function settleExtra()
        for _, e in ipairs(g.extra or {}) do
            if not e.done and e.progress >= e.target then
                if G.SIDE[e.kind].special then g.wins = (g.wins or 0) + 1 end
                reward(e)
            end
        end
    end
    -- side goals of an older month, reached just before it ended
    if g ~= nil and g.extraMonth ~= nil and g.extraMonth ~= month then
        settleExtra()
        g.extra = nil
    end
    local newMain, last = false, G.phasingOut()
    if g == nil or g.kind == nil or g.month ~= month then
        -- reached just before the month ended or while nobody was online: the bonus still comes
        if g ~= nil and g.kind ~= nil then settle() end
        if not last then
            g = G.next(farmId, g, snap, month)
            newMain = g.kind ~= nil
        elseif g ~= nil then
            g.kind = nil -- the month of the last goal is over
        end
    end
    if g == nil then return out end
    -- also in the middle of a month: a savegame without side goals gets them at once
    local newExtra = not last and g.extraMonth ~= month and G.nextExtra(farmId, g, snap, month) or {}
    if #newExtra > 0 then
        local message = { "sr_goal_newAll" }
        if newMain then message[#message + 1] = string.format("%s:%.0f", g.kind, g.target) end
        for _, e in ipairs(newExtra) do message[#message + 1] = string.format("%s:%.0f", e.kind, e.target) end
        out[#out + 1] = message
    elseif newMain then
        out[#out + 1] = { "sr_goal_new_" .. g.kind, D.thousands(g.target), D.thousands(g.reward) }
    end
    if g.kind ~= nil then
        if g.kind == "factories" and not g.done then g.progress = countRunning(snap) end
        settle()
    end
    settleExtra()
    return out
end

---Server: money came in. Buying animals counts against the goal: buying and selling the same animals is no sale
function G.onMoney(farm, amount, moneyType)
    local statistic = type(moneyType) == "table" and moneyType.statistic or ""
    local isPurchase = statistic == "newAnimalsCost" and type(amount) == "number" and amount < 0
    if g_server == nil or type(amount) ~= "number" or not isPurchase and (amount <= 0 or not G.SALES[statistic]) then return end
    local farmId = farm.farmId
    if not B.isRealFarm(farmId) then return end
    local g = tally(farmId)
    if amount > 0 and statistic ~= "soldAnimals" then ServerRulesGuide.mark(farmId, "s") end
    local by = COUNT_BY[statistic]
    if by ~= nil then
        local counted = amount
        if statistic == "soldAnimals" then
            local old = math.min(g.stockOld or 0, amount)
            g.stockOld, counted = (g.stockOld or 0) - old, amount - old
        end
        g.count[by] = g.count[by] + counted
        G.refresh(g)
    end
    local month = G.month()
    if g.salesMonth ~= month then
        g.bought, g.boughtOld = carried(g, month)
        g.prevSales, g.sales, g.salesMonth = g.sales or 0, 0, month
    end
    -- bought = animals bought this month that no sale has paid for yet: the next sales cover them first
    if amount < 0 then
        local covered = math.min(g.sales or 0, -amount)
        g.bought, amount = (g.bought or 0) - amount - covered, -covered
    else
        -- animals bought last month only count against animals sold now, never against the harvest
        local old = statistic == "soldAnimals" and math.min(g.boughtOld or 0, amount) or 0
        g.boughtOld, amount = (g.boughtOld or 0) - old, amount - old
        local covered = math.min(g.bought or 0, amount)
        g.bought, amount = (g.bought or 0) - covered, amount - covered
    end
    if amount == 0 then return end
    g.sales = (g.sales or 0) + amount
    if g.kind == "sales" and g.month == month and not g.done then g.progress = math.max(0, g.progress + amount) end
    ServerRulesBoardCommon.add(farmId, "sales", amount)
end

---Server: a selling station bought a good (stones, garden, honey, fish count in litres)
function G.onSold(farmId, fillTypeIndex, liters)
    if g_server == nil or not G.enabled() or type(liters) ~= "number" or liters <= 0 or not B.isRealFarm(farmId) then return end
    local name = fillName(fillTypeIndex)
    local g = nil
    for kind, goods in pairs(G.GOODS) do
        if name ~= nil and goods[name] then
            g = g or tally(farmId)
            g.count[kind] = g.count[kind] + liters
        end
    end
    if g ~= nil then G.refresh(g) end
end

---The sale of the game first, its result is passed on unchanged
function G.sellFillType(station, superFunc, farmId, liters, fillTypeIndex, ...)
    local function after(...)
        pcall(G.onSold, farmId, fillTypeIndex, liters)
        return ...
    end
    return after(superFunc(station, farmId, liters, fillTypeIndex, ...))
end

---Server: a contract is finished
function G.onMissionFinished(mission, finishState)
    if g_server == nil or mission == nil or MissionFinishState == nil or finishState ~= MissionFinishState.SUCCESS then return end
    ServerRulesBoardCommon.add(mission.farmId, "missions", 1)
    if mission.farmId ~= nil and B.isRealFarm(mission.farmId) then
        local t = tally(mission.farmId)
        t.count.jobs = t.count.jobs + 1
        ServerRulesGuide.mark(mission.farmId, "j")
        local name = missionType(mission)
        if name ~= nil then
            t.jobKinds[name] = true
            if isForestJob(name) then t.count.forest = t.count.forest + 1 end
        end
        G.refresh(t)
    end
    local g = G.farms[mission.farmId or 0]
    if g ~= nil and g.kind == "missions" and g.month == G.month() and not g.done then g.progress = g.progress + 1 end
end

---A farm was deleted: a new farm with the same number starts fresh
function G.onFarmDeleted(farmId)
    if farmId == nil then return end
    G.farms[farmId], B.custom[farmId], B.claims[farmId], B.farms[farmId], B.fieldStates[farmId] = nil, nil, nil, nil, nil
    ServerRulesBoardCommon.onFarmDeleted(farmId)
    ServerRulesGuide.onFarmDeleted(farmId)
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

if SellingStation ~= nil and SellingStation.sellFillType ~= nil and Utils ~= nil and Utils.overwrittenFunction ~= nil then
    SellingStation.sellFillType = Utils.overwrittenFunction(SellingStation.sellFillType, G.sellFillType)
end

if Farm ~= nil and Farm.changeBalance ~= nil then
    Farm.changeBalance = Utils.appendedFunction(Farm.changeBalance, function(farm, amount, moneyType)
        pcall(G.onMoney, farm, amount, moneyType)
    end)
end

---------------------------------------------------------------------------------------------------
-- savegame (inside serverRules-board.xml)

local INTS = { "month", "target", "reward", "wins", "streak", "salesMonth", "bought", "boughtOld", "stockOld" }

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
        if g.extraMonth ~= nil then setXMLInt(xml, key .. "#extraMonth", g.extraMonth) end
        if g.sonderJahr ~= nil then setXMLInt(xml, key .. "#sonderJahr", g.sonderJahr) end
        for i, e in ipairs(g.extra or {}) do
            local sub = string.format("%s.extra(%d)", key, i - 1)
            setXMLString(xml, sub .. "#kind", e.kind)
            setXMLInt(xml, sub .. "#target", e.target)
            setXMLInt(xml, sub .. "#reward", e.reward)
            setXMLString(xml, sub .. "#progress", string.format("%.0f", math.floor(e.progress)))
            setXMLBool(xml, sub .. "#done", e.done == true)
        end
        if g.count ~= nil and g.countMonth ~= nil then
            setXMLInt(xml, key .. ".count#month", g.countMonth)
            for _, name in ipairs(COUNTS) do setXMLString(xml, key .. ".count#" .. name, string.format("%.0f", g.count[name])) end
            local kinds = {}
            for name in pairs(g.jobKinds) do kinds[#kinds + 1] = name end
            table.sort(kinds)
            setXMLString(xml, key .. ".count#kinds", table.concat(kinds, ","))
        end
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
            g.extraMonth, g.sonderJahr = getXMLInt(xml, key .. "#extraMonth"), getXMLInt(xml, key .. "#sonderJahr")
            g.extra = {}
            local i = 0
            while true do
                local sub = string.format("%s.extra(%d)", key, i)
                if not hasXMLProperty(xml, sub) then break end
                local e = { kind = getXMLString(xml, sub .. "#kind"), done = getXMLBool(xml, sub .. "#done") == true,
                    target = getXMLInt(xml, sub .. "#target") or 0, reward = getXMLInt(xml, sub .. "#reward") or 0,
                    progress = tonumber(getXMLString(xml, sub .. "#progress") or "") or 0 }
                if G.SIDE[e.kind or ""] ~= nil and e.target > 0 then g.extra[#g.extra + 1] = e end
                i = i + 1
            end
            g.countMonth = getXMLInt(xml, key .. ".count#month")
            if g.countMonth ~= nil then
                g.count, g.jobKinds = {}, {}
                for _, name in ipairs(COUNTS) do g.count[name] = tonumber(getXMLString(xml, key .. ".count#" .. name) or "") or 0 end
                for name in string.gmatch(getXMLString(xml, key .. ".count#kinds") or "", "[^,]+") do g.jobKinds[name] = true end
            end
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

---Records of the side goals, one each
function G.sideRecords(farmId)
    local out, g = {}, G.farms[farmId]
    if g == nil or not G.enabled() or g.extraMonth ~= G.month() then return out end
    for _, e in ipairs(g.extra or {}) do
        out[#out + 1] = { "N", e.kind, e.target, math.floor(e.progress), e.reward, e.done and "1" or "0" }
    end
    return out
end

function G.sideFromRecord(x)
    if G.SIDE[x[2]] == nil then return nil end
    return { kind = x[2], target = tonumber(x[3]) or 1, progress = tonumber(x[4]) or 0, reward = tonumber(x[5]) or 0, done = x[6] == "1", side = true }
end

---Entry of the list "to do": main goal, side goal or special task. last = no further goal follows (village board)
function G.entry(g, last)
    local target, progress = D.thousands(g.target), D.thousands(math.min(g.progress, g.target))
    local money = g.kind == "sales" or G.SIDE[g.kind] ~= nil and G.SIDE[g.kind].money
    local state = g.done and T("sr_goal_reached") or T(money and "sr_goal_ofMoney" or "sr_goal_of", progress, target)
    local percent = math.floor(math.min(1, g.progress / math.max(1, g.target)) * 100)
    local rows = {
        { "row", T("sr_board_progress"), g.done and state or state .. " (" .. percent .. " %)", nil, g.done and "good" or nil },
        { "row", T("sr_goal_reward"), T("sr_goal_money", D.thousands(g.reward)) },
    }
    if not g.side and g.wins > 0 then rows[#rows + 1] = { "row", T("sr_goal_wins"), tostring(g.wins) } end
    if not g.side and g.streak > 1 then rows[#rows + 1] = { "row", T("sr_goal_streak"), T("sr_goal_months", g.streak), nil, "good" } end
    rows[#rows + 1] = { "text", "" }
    rows[#rows + 1] = { "text", T(g.done and (last and "sr_goal_lastDone" or "sr_goal_help_done") or "sr_goal_help_" .. g.kind) }
    if not g.done then rows[#rows + 1] = { "text", T(last and "sr_goal_last" or "sr_goal_help") } end
    rows[#rows + 1] = { "text", T("sr_goal_who") }
    if ServerRulesGuide.has("hw") then rows[#rows + 1] = { "text", T("sr_goal_whoHw") } end
    return { key = g.side and "goal:" .. g.kind or "goal", title = G.title(g.kind, g.target), status = state, color = g.done and "good" or nil, rows = rows }
end
