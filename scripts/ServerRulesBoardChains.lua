-- FS25_ServerRules - "Unser Hof": ladders ("you have wheat > flour, next step: the farm kitchen") and the three lines
-- "what next" at the top of the list "to do" (players' PCs only, display only). Every arrow of a ladder is one recipe.

ServerRulesBoardChains = { MAX = 3, STEPS = 3 }
local C = ServerRulesBoardChains
local N = ServerRulesBoardRecipes
local F = ServerRulesBoardFields

local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

local function set(words)
    local out = {}
    for word in string.gmatch(words, "%S+") do out[word] = true end
    return out
end

-- which side of the farm a good belongs to; everything else is the field
C.STALL = set("MILK GOATMILK BUFFALOMILK EGG WOOL HONEY MANURE LIQUIDMANURE BUTTER CHEESE GOATCHEESE AGEGOATCHEESE BUFFALOMOZZARELLA "
    .. "GORGONZOLA YOGHURT MILK_BOTTLED HM_CELLARCHEESE HM_FRESHWHEY")
C.WOOD = set("WOOD WOODCHIPS FIREWOOD BOARDS PLANKS WOODBEAM")
C.AREAS = { "acker", "stall", "wald" }
-- animal feed is no next step: which animals a farm has cannot be told here, so it comes after everything else
C.FEED = set("PIGFOOD FORAGE MINERAL_FEED FERTILIZER")

function C.area(name)
    if C.STALL[name] then return "stall" end
    if C.WOOD[name] then return "wald" end
    return "acker"
end

---Money and water are no step of a ladder
local function isStep(name)
    return name ~= "WATER" and string.find(name, "COIN", 1, true) == nil
end

---How many goods of a recipe the farm does not have yet; what the ladder has made so far counts as there
local function missing(e, have, path)
    local count = 0
    for _, name in ipairs(e.inputs) do
        if name ~= "WATER" and not have[name] and not path[name] then count = count + 1 end
    end
    return count
end

---The recipe that follows a good. Preference: no animal feed, ours, the fewest missing goods, the farm owns the
-- building, the cheaper one, it goes further, the name.
local function choose(recipes, used, name, path, have)
    local best, bestKey = nil, nil
    for _, e in ipairs(recipes) do
        local takes = false
        for _, i in ipairs(e.inputs) do takes = takes or i == name end
        local out = takes and e.outputs[1] or nil
        if out ~= nil and isStep(out) and not path[out] and N.titlesOf(e.inputs) ~= nil and N.titlesOf(e.outputs) ~= nil then
            local _, price = N.building(e)
            local key = string.format("%d%d%02d%d%012.0f%d%s", C.FEED[out] and 1 or 0, N.isOurs(e) and 0 or 1,
                missing(e, have, path), e.owned and 0 or 1, price, used[out] and 0 or 1, e.file .. out)
            if bestKey == nil or key < bestKey then best, bestKey = e, key end
        end
    end
    return best
end

---The ladder that starts with a good: { start, goods = {names}, steps = {recipes} }; nil without a step
function C.ladder(recipes, used, start, have)
    local goods, steps, path = { start }, {}, { [start] = true }
    while #steps < C.STEPS do
        local e = choose(recipes, used, goods[#goods], path, have or {})
        if e == nil then break end
        steps[#steps + 1] = e
        goods[#goods + 1] = e.outputs[1]
        path[e.outputs[1]] = true
    end
    if #steps == 0 then return nil end
    return { start = start, goods = goods, steps = steps }
end

---Goods of the farm in the order of the ladders: most in store first, then the crops of the fields
function C.starts(stock, has)
    local list = {}
    for name in pairs(has) do
        if isStep(name) then list[#list + 1] = name end
    end
    table.sort(list, function(a, b)
        local x, y = stock[a] or 0, stock[b] or 0
        if x ~= y then return x > y end
        return a < b
    end)
    return list
end

---At most MAX ladders, at least one for each side of the farm that has one; those that start with feed come last
function C.build(recipes, stock, has)
    local used = {}
    for _, e in ipairs(recipes) do
        for _, i in ipairs(e.inputs) do used[i] = true end
    end
    local all, feed = {}, {}
    for _, name in ipairs(C.starts(stock, has)) do
        local ladder = C.ladder(recipes, used, name, has)
        if ladder ~= nil then
            ladder.area = C.area(name)
            local to = C.FEED[ladder.goods[2]] and feed or all
            to[#to + 1] = ladder
        end
    end
    local out, taken, ends = {}, {}, {}
    local function take(ladder)
        local last = ladder.goods[#ladder.goods]
        if #out >= C.MAX or taken[ladder] or ends[last] then return false end
        taken[ladder], ends[last] = true, true
        out[#out + 1] = ladder
        return true
    end
    for _, list in ipairs({ all, feed }) do
        for _, area in ipairs(C.AREAS) do
            for _, ladder in ipairs(list) do
                if ladder.area == area and take(ladder) then break end
            end
        end
        for _, ladder in ipairs(list) do take(ladder) end
    end
    return out
end

local function money(value)
    value = math.floor((value or 0) + 0.5)
    if g_i18n ~= nil and g_i18n.formatMoney ~= nil then
        local ok, text = pcall(g_i18n.formatMoney, g_i18n, value, 0, true, true)
        if ok and type(text) == "string" then return text end
    end
    return ServerRulesBoardData.thousands(value) .. " \226\130\172"
end

local function place(e)
    local name, price = N.building(e)
    if e.owned then return name, T("sr_recipe_owned") end
    return name, price > 0 and money(price) or T("sr_recipe_onMap")
end

---The first step the farm cannot do yet (else the last one) as one sentence
function C.nextText(ladder)
    local at = #ladder.steps
    for i, e in ipairs(ladder.steps) do
        if not e.owned then at = i break end
    end
    local e, name = ladder.steps[at], ladder.goods[at]
    local building, price = place(e)
    local others = N.titlesOf(e.inputs, name) or {}
    if #others == 0 then return T("sr_chain_nextOnly", building, price) end
    return T("sr_chain_next", building, price, table.concat(others, ", "))
end

local function titles(ladder)
    local out = N.titlesOf(ladder.goods)
    return out or ladder.goods
end

local function entry(ladder)
    local names = titles(ladder)
    local rows = { { "text", T("sr_chain_have", table.concat(names, " > ")) }, { "text", C.nextText(ladder) }, { "text", "" } }
    for i, e in ipairs(ladder.steps) do
        rows[#rows + 1] = { "header", names[i + 1], "", e.new and "+" or "" }
        N.buildingRows(rows, e, N.titlesOf(e.inputs, ladder.goods[i]) or {})
    end
    return { key = "chain:" .. ladder.start, title = names[1] .. " > " .. names[2], status = "", rows = rows }
end

---The ladders of a farm. Kept until the recipes change, or the goods of the farm do (looked at once a minute).
local function ladders(farmId, fields)
    local recipes, time = N.allRecipes(farmId), g_time or 0
    local k = C.cache
    if k ~= nil and (k.farmId ~= farmId or k.recipes ~= recipes) then k = nil end
    if k ~= nil and time >= k.time and time - k.time < N.CACHE_MS then return k.list end
    local stock, has = N.stock(farmId), N.has(farmId, fields)
    local goods = table.concat(C.starts(stock, has), " ")
    if k == nil or k.goods ~= goods then
        k = { farmId = farmId, recipes = recipes, goods = goods, list = C.build(recipes, stock, has) }
        C.cache = k
    end
    k.time = time
    return k.list
end

---Entries of the group "next steps" (empty on the dedicated server, without a farm and on any error)
function C.entries(farmId, model)
    if g_dedicatedServer ~= nil or farmId == nil or farmId == 0 then return {} end
    local ok, list = pcall(function()
        local out = {}
        for _, ladder in ipairs(ladders(farmId, model.fields)) do out[#out + 1] = entry(ladder) end
        return out
    end)
    if ok then return list end
    if not C.warned then
        C.warned = true
        ServerRules.log("Unser Hof: Leitern: %s", tostring(list))
    end
    return {}
end

---------------------------------------------------------------------------------------------------
-- the three lines "what next"

local function ladderOf(list, area)
    for _, ladder in ipairs(list) do
        if ladder.area == area then return ladder end
    end
    return nil
end

local function ladderText(ladder)
    local names = titles(ladder)
    return names[1] .. " > " .. names[2]
end

local function ladderRows(ladder)
    return { T("sr_chain_have", ladderText(ladder)), C.nextText(ladder) }
end

---Field work first, then wood (only without a crop), then the next step of a ladder
local function fieldLine(model, list)
    local jobs = {}
    for i, t in ipairs(model.tasks) do
        if t.key == "field" and t.args[2] ~= "fert" then jobs[#jobs + 1] = { t = t, order = (F.PRIO[t.args[2]] or 9) * 1000 + i } end
    end
    table.sort(jobs, function(a, b) return a.order < b.order end)
    if jobs[1] ~= nil then
        local a = jobs[1].t.args
        return { what = T("sr_board_fieldName", a[1]) .. ": " .. F.jobText(a[2], a[3]), field = a[1] }
    end
    local growing = false
    for _, f in ipairs(model.fields) do growing = growing or (tonumber(f.fruit) or 0) > 0 end
    local ladder = not growing and ladderOf(list, "wald") or ladderOf(list, "acker")
    if ladder ~= nil then return { what = ladderText(ladder), more = ladderRows(ladder) } end
    return { what = T(growing and "sr_next_wait" or "sr_next_field") }
end

---A stable that needs something, then something to collect, then the next step of a ladder
local function stallLine(model, list)
    for _, s in ipairs(model.stables) do
        local lacking = {}
        for what in string.gmatch(s.missing or "", "[^,]+") do lacking[#lacking + 1] = T("sr_board_" .. what) end
        if #lacking > 0 then
            return { what = s.name .. ": " .. T("sr_board_lacks", table.concat(lacking, ", ")), x = s.x, z = s.z }
        end
    end
    for _, s in ipairs(model.stables) do
        for _, info in ipairs(s.infos or {}) do
            if info.out and info.percent >= ServerRulesBoardData.FULL then
                return { what = s.name .. ": " .. T("sr_board_collect", info.title), x = s.x, z = s.z }
            end
        end
    end
    local ladder = ladderOf(list, "stall")
    if ladder ~= nil then return { what = ladderText(ladder), more = ladderRows(ladder) } end
    return { what = T(#model.stables > 0 and "sr_board_allGood" or "sr_next_animals") }
end

---A goal that all can work on: the one of all farms, else the one of the farm
local function bothLine(model)
    local c, g = model.common, model.goal
    if c ~= nil and not c.done then return { what = ServerRulesBoardCommon.entry(c).title } end
    if g ~= nil and not g.done then return { what = ServerRulesBoardGoal.title(g.kind, g.target) } end
    return { what = T("sr_next_offers") }
end

---Entries at the top of "to do": field, animals, together. Nothing for a farm without fields, stables and goals
function C.nextLines(model, farmId)
    if farmId == nil or farmId == 0 then return {} end
    if #model.fields + #model.stables == 0 and model.goal == nil and model.common == nil then return {} end
    local ok, out = pcall(function()
        local list = g_dedicatedServer == nil and ladders(farmId, model.fields) or {}
        local lines = {}
        for _, x in ipairs({ { "acker", fieldLine }, { "stall", stallLine }, { "both", bothLine } }) do
            local line = x[2](model, list)
            local rows = {}
            for _, text in ipairs(line.more or { line.what }) do
                if text ~= line.what then rows[#rows + 1] = { "text", text } end     -- the status says it already
            end
            lines[#lines + 1] = { key = "next:" .. x[1], title = T("sr_next_" .. x[1]), status = line.what, rows = rows,
                x = line.x, z = line.z, field = line.field }
        end
        return lines
    end)
    if ok then return out end
    if not C.warnedNext then
        C.warnedNext = true
        ServerRules.log("Unser Hof: Als Naechstes: %s", tostring(out))
    end
    return {}
end
