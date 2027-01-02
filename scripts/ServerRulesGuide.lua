-- FS25_ServerRules - "Unser Hof", tab "Help": first steps, where to find what, short explanations.
-- The server remembers per farm which first steps were ever done; the texts are built on the player's PC.
-- No amounts, deadlines or thresholds here, and nothing about coming events.

ServerRulesGuide = {}
local H = ServerRulesGuide
local B = ServerRulesBoard
local function T(key, ...) return ServerRulesBoardData.text(key, ...) end

H.MODS = { hw = "FS25_Hofwirtschaft", ak = "FS25_Auftragsketten", hm = "FS25_Hofmarke", hk = "FS25_Hofkatzen" }

-- The contents. needs / without = "hw", "ak", "hm" or "hk": shown only with / without that mod.
-- Step: { id, flag of the server (nil = being on a farm), brett = only with (true) / without (false) the village board,
--   place = { { text key, needs, without } } }
H.STEPS = {
    { id = "farm", place = { { "farm" } } },
    { id = "job", flag = "j", place = { { "jobAk", needs = "ak" }, { "jobGame", without = "ak" } } },
    { id = "sale", flag = "s", place = { { "sale" } } },
    { id = "goal", flag = "g", brett = false, place = { { "goal" } } },
    { id = "zettel", flag = "z", brett = true, place = { { "goal" } } },
    { id = "month", flag = "m", place = { { "month" } } },
    { id = "own", flag = "o", place = { { "own" } } },
}
-- Question: left sr_guide_q_<id>, right one text sr_guide_a_<key> per line
H.QUESTIONS = {
    { id = "pages", lines = { { "pagesHof" }, { "pagesAk", needs = "ak" }, { "pagesHw", needs = "hw" } } },
    { id = "soon", needs = "hw", lines = { { "soon" } } },
    { id = "todo", brett = false, lines = { { "todo" } } },
    { id = "todo", brett = true, lines = { { "todoBrett" } } },
    { id = "board", brett = true, lines = { { "board" }, { "boardCounts" } } },
    { id = "how", brett = true, needs = "hw", lines = { { "how" }, { "howBig" } } },
    { id = "pets", needs = "hk", lines = { { "pets" }, { "petsPlace" } } },
    { id = "offers", lines = { { "offersAk", needs = "ak" }, { "offersGame", without = "ak" } } },
    { id = "running", lines = { { "runningAk", needs = "ak" }, { "runningGame", without = "ak" } } },
    { id = "miss", needs = "ak", lines = { { "miss" }, { "missSpecial" } } },
    { id = "machine", needs = "hw", lines = { { "machine" } } },
    { id = "build", needs = "hw", lines = { { "build" } } },
    { id = "culture", needs = "hw", lines = { { "culture" } } },
    { id = "credit", needs = "hw", lines = { { "credit" } } },
    { id = "promise", needs = "hw", lines = { { "promise" } } },
    { id = "change", needs = "hw", lines = { { "change" } } },
    { id = "make", lines = { { "make" } } },
    { id = "market", needs = "ak", lines = { { "market" } } },
    { id = "solar", lines = { { "solar" } } },
}
-- New on the farm: left sr_guide_n_<id>, right sr_guide_nt_<id>; the buildings only with FS25_Hofmarke
H.NEW = {
    { id = "what" }, { id = "where" }, { id = "inside" }, { id = "kiosk" },
    { id = "hofkueche", needs = "hm" }, { id = "gartenkueche", needs = "hm" }, { id = "packstube", needs = "hm" },
    { id = "webstube", needs = "hm" }, { id = "reifekeller", needs = "hm" }, { id = "futterkueche", needs = "hm" },
    { id = "hofbrauerei", needs = "hm" }, { id = "hofladen", needs = "hm" },
}
-- Word: left sr_guide_w_<id>, right sr_guide_t_<id>
H.TERMS = {
    { id = "month" },
    { id = "paper", needs = "hw" }, { id = "rules", needs = "hw" }, { id = "grace", needs = "hw" },
    { id = "winter", needs = "hw" }, { id = "inspection", needs = "hw" }, { id = "overdraft", needs = "hw" },
    { id = "pause", needs = "hw" }, { id = "room", needs = "hw" }, { id = "baserate", needs = "hw" },
    { id = "discount", needs = "hw" }, { id = "chain", needs = "ak" }, { id = "cultivate" },
    { id = "fixed", needs = "ak" }, { id = "luck", needs = "hw" }, { id = "outlook", needs = "hw" },
}

function H.has(mod)
    return g_modIsLoaded ~= nil and g_modIsLoaded[H.MODS[mod]] == true
end

local function fits(x)
    return (x.needs == nil or H.has(x.needs)) and (x.without == nil or not H.has(x.without))
end

---------------------------------------------------------------------------------------------------
-- server: what a farm has done at least once

function H.reset()
    H.farms = {} -- farmId -> { flags = { j = true, ... }, since = month of the first look, legacy }
end
H.reset()

local function farm(farmId)
    local h = H.farms[farmId]
    if h == nil then
        h = { flags = {} }
        H.farms[farmId] = h
    end
    return h
end

function H.mark(farmId, flag)
    if B.isRealFarm(farmId) then farm(farmId).flags[flag] = true end
end

function H.onFarmDeleted(farmId)
    H.farms[farmId] = nil
end

-- income from own harvest and goods (names of the game's own finance list)
H.SOLD = { harvestIncome = true, soldProducts = true, soldMilk = true, soldBales = true, soldWool = true, soldWood = true, soldAnimals = true }

---Every look at the farm; what the goals already know counts too (history of a running farm)
function H.update(farmId, snap)
    if not B.isRealFarm(farmId) then return end
    local h = farm(farmId)
    local f = h.flags
    local month = ServerRulesBoardGoal.month()
    if month ~= nil then
        h.since = h.since or month
        local env = g_currentMission.environment
        -- a farm from before this page: the world is past its first day
        if month > h.since or h.legacy and (env.currentMonotonicDay or 1) > 1 then f.m = true end
    end
    local g = ServerRulesBoardGoal.farms[farmId]
    if g ~= nil then
        if (g.wins or 0) > 0 then f.g = true end
        for _, e in ipairs(g.extra or {}) do
            if e.done then f.g = true end
        end
        local c = g.count or {}
        if (c.jobs or 0) > 0 or g.kind == "missions" and g.done then f.j = true end
        if (c.products or 0) + (c.milk or 0) + (c.wood or 0) + (c.bales or 0) > 0
            or h.legacy and ((g.sales or 0) > 0 or (g.prevSales or 0) > 0) then f.s = true end
    end
    -- what the game itself has counted for this farm, also from before this page existed
    pcall(function()
        local stats = g_farmManager:getFarmById(farmId).stats
        local missions = stats.statistics.missionCount
        if (tonumber(type(missions) == "table" and missions.total or missions) or 0) > 0 then f.j = true end
        local function sold(t)
            for name in pairs(H.SOLD) do
                if (tonumber(t[name]) or 0) > 0 then f.s = true end
            end
        end
        sold(stats.finances or {})
        for _, old in ipairs(stats.financesHistory or {}) do sold(old) end
    end)
    for _, field in ipairs(snap.fields or {}) do
        if (tonumber(field.fruit) or 0) > 0 then f.o = true end
    end
    for _, stable in ipairs(snap.stables or {}) do
        if (tonumber(stable.count) or 0) > 0 then f.o = true end
    end
end

---Server: the village board says a farm finished a note (g_currentMission.hofZettelGeschafft)
function H.noteDone(farmId)
    if B.isRealFarm(farmId) then H.mark(farmId, "z") end
end

---Record for the players of the farm: "H", flags, goals of the month on, village board runs
function H.record(farmId)
    local h = H.farms[farmId]
    local list = {}
    for _, step in ipairs(H.STEPS) do
        if step.flag ~= nil and h ~= nil and h.flags[step.flag] then list[#list + 1] = step.flag end
    end
    return "H", table.concat(list), ServerRulesBoardGoal.enabled() and "1" or "0", ServerRulesBoardGoal.phasingOut() and "1" or "0"
end

function H.fromRecord(x)
    return { flags = x[2] or "", goals = x[3] ~= "0", brett = x[4] == "1" }
end

---------------------------------------------------------------------------------------------------
-- savegame (inside serverRules-board.xml)

function H.save(xml, root)
    setXMLInt(xml, root .. "#guide", 1)
    local n = 0
    for farmId, h in pairs(H.farms) do
        local key = string.format("%s.guide(%d)", root, n)
        setXMLInt(xml, key .. "#farmId", farmId)
        local flags = {}
        for flag in pairs(h.flags) do flags[#flags + 1] = flag end
        table.sort(flags)
        setXMLString(xml, key .. "#flags", table.concat(flags))
        if h.since ~= nil then setXMLInt(xml, key .. "#since", h.since) end
        if h.legacy then setXMLBool(xml, key .. "#legacy", true) end
        n = n + 1
    end
end

---Call after the goals are loaded: a savegame without this page takes its farms from them
function H.load(xml, root)
    if getXMLInt(xml, root .. "#guide") == nil then
        for farmId in pairs(ServerRulesBoardGoal.farms) do farm(farmId).legacy = true end
        return
    end
    local n = 0
    while true do
        local key = string.format("%s.guide(%d)", root, n)
        if not hasXMLProperty(xml, key) then break end
        local farmId = getXMLInt(xml, key .. "#farmId")
        if farmId ~= nil then
            local h = farm(farmId)
            for flag in string.gmatch(getXMLString(xml, key .. "#flags") or "", "%a") do h.flags[flag] = true end
            h.since = getXMLInt(xml, key .. "#since")
            h.legacy = getXMLBool(xml, key .. "#legacy") == true or nil
        end
        n = n + 1
    end
end

---------------------------------------------------------------------------------------------------
-- entries of the tab

---First steps of the farm; nil without a farm or without data of the server
function H.firstSteps(model)
    local farmId = g_currentMission ~= nil and g_currentMission.getFarmId ~= nil and g_currentMission:getFarmId() or nil
    local state = model.guide
    if state == nil or farmId == nil or not B.isRealFarm(farmId) then return nil end
    local rows, done, total = {}, 0, 0
    for _, step in ipairs(H.STEPS) do
        if (step.brett == nil or step.brett == state.brett) and (step.id ~= "goal" or state.goals) then
            local ok = step.flag == nil or string.find(state.flags, step.flag, 1, true) ~= nil
            local place = ""
            for _, p in ipairs(step.place) do
                if fits(p) then place = T("sr_guide_p_" .. p[1]) end
            end
            total = total + 1
            if ok then done = done + 1 end
            rows[#rows + 1] = { "three", T("sr_guide_s_" .. step.id), place, T(ok and "sr_guide_done" or "sr_guide_open"), ok and "good" or nil }
        end
    end
    local all = done == total
    return { key = "guide:steps", title = T(all and "sr_guide_stepsDone" or "sr_guide_steps"),
        status = T("sr_guide_count", done, total), color = all and "good" or nil, rows = rows }, all
end

---Left list of the tab
function H.entries(model)
    local list = {}
    local function group(key) list[#list + 1] = { header = true, title = T(key) } end
    local steps, all = H.firstSteps(model)
    local brett = model.guide ~= nil and model.guide.brett == true
    local function first()
        group("sr_guide_group_steps")
        list[#list + 1] = steps
    end
    if steps ~= nil and not all then first() end
    group("sr_guide_group_new")
    for _, n in ipairs(H.NEW) do
        if fits(n) then
            list[#list + 1] = { key = "guide:n:" .. n.id, title = T("sr_guide_n_" .. n.id), status = "",
                rows = { { "text", T("sr_guide_nt_" .. n.id) } } }
        end
    end
    group("sr_guide_group_where")
    for _, q in ipairs(H.QUESTIONS) do
        if fits(q) and (q.brett == nil or q.brett == brett) then
            local rows = {}
            for _, line in ipairs(q.lines) do
                if fits(line) then rows[#rows + 1] = { "text", T("sr_guide_a_" .. line[1]) } end
            end
            list[#list + 1] = { key = "guide:q:" .. q.id, title = T("sr_guide_q_" .. q.id), status = "", rows = rows }
        end
    end
    group("sr_guide_group_words")
    for _, w in ipairs(H.TERMS) do
        if fits(w) then
            list[#list + 1] = { key = "guide:w:" .. w.id, title = T("sr_guide_w_" .. w.id), status = "",
                rows = { { "text", T("sr_guide_t_" .. w.id) } } }
        end
    end
    if steps ~= nil and all then first() end
    return list
end
